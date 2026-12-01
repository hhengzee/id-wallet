import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/models/document.dart';
import 'package:id_wallet/services/ocr/ocr_models.dart';
import 'package:id_wallet/services/ocr/parser_registry.dart';
import 'package:id_wallet/services/ocr/parsers/bank_card_parser.dart';
import 'package:id_wallet/services/ocr/schemas.dart';
import 'package:id_wallet/services/ocr/text_utils.dart';
import 'package:id_wallet/services/ocr/type_detector.dart';
import 'package:id_wallet/services/ocr/validators.dart';

/// 测试用识别行（置信度 0.9，除非特别指定）。
List<OcrLine> lines(List<String> texts, {double confidence = 0.9}) =>
    texts.map((t) => OcrLine(text: t, confidence: confidence)).toList();

/// Luhn-valid test card numbers, generated at runtime from fixed test
/// prefixes (never real card numbers). Prefixes keep their BIN meaning
/// (622202 → ICBC, 622588 → CMB, 999999/61 → unknown, 4 → Visa).
String _withCheckDigit(String prefix) {
  for (var d = 0; d <= 9; d++) {
    final candidate = '$prefix$d';
    if (luhnCheck(candidate)) return candidate;
  }
  throw StateError('no Luhn check digit for $prefix');
}

/// Same number with the check digit shifted (guaranteed Luhn failure).
String _flipCheckDigit(String number, int by) =>
    '${number.substring(0, number.length - 1)}'
    '${(int.parse(number[number.length - 1]) + by) % 10}';

String _grouped(String number) =>
    '${number.substring(0, 4)} ${number.substring(4, 8)} '
    '${number.substring(8, 12)} ${number.substring(12, 16)}';

final _icbc16 = _withCheckDigit('622202123456789');
final _icbc16Fail = _flipCheckDigit(_icbc16, 1);
final _icbc16Grouped = _grouped(_icbc16);
final _icbc16FailGrouped = _grouped(_icbc16Fail);
final _cmb16 = _withCheckDigit('622588012345678');
final _cmb16Grouped = _grouped(_cmb16);
final _cmb18 = _withCheckDigit('62258801234567890');
final _cmb19 = _withCheckDigit('622588012345678901');
final _cmb19Fail = _flipCheckDigit(_cmb19, 1);
final _unknown19 = _withCheckDigit('611111111111111111');
final _cmbBin = _withCheckDigit('622588123456789');
final _unknownBin = _withCheckDigit('999999123456789');
final _bocBin = _withCheckDigit('621660012345678');
final _bocVisa16 = _withCheckDigit('456351123456789');
final _bocVisa16Grouped = _grouped(_bocVisa16);
final _len17 = _cmb18.substring(0, 17);
final _visaBase = _withCheckDigit('411111111111111');
final _visaGrouped = _grouped(_visaBase);
final _visaFragA = _visaGrouped.substring(0, 9);
final _visaFragB = _visaGrouped.substring(10, 19);
final _visaMisread1 = '${_visaGrouped.substring(0, 14)} 11l1';
final _visaMisread3 = '${_visaGrouped.substring(0, 14)} 1lll';
final _unionpay16 = _withCheckDigit('620000000000000');
final _mc51 = _withCheckDigit('510000000000000');
final _mc2221 = _withCheckDigit('222100000000000');
final _jcb = _withCheckDigit('353011133330000');
final _amex = _withCheckDigit('340000000000000');
final _discover = _withCheckDigit('601100000000000');
final _unknownGrouped = _grouped(_withCheckDigit('999999999999999'));

void main() {
  group('身份证号校验（GB11643）', () {
    test('合法 18 位通过', () {
      expect(validateIdNumber('110101199001011237'), isNull);
    });

    test('校验码错误被发现', () {
      expect(validateIdNumber('110101199001011234'), '校验码不正确');
    });

    test('长度错误', () {
      expect(validateIdNumber('11010119900101123'), '长度应为 15 或 18 位');
      expect(validateIdNumber('1101011990010112378'), '长度应为 15 或 18 位');
    });

    test('非法字符', () {
      expect(validateIdNumber('11010119900101123A'), '末位应为数字或 X');
      expect(validateIdNumber('1101011990010112X7'), '含有非法字符');
    });

    test('出生日期无效', () {
      // 1990 年 13 月 40 日。
      expect(validateIdNumber('110101199013401237'), '出生日期无效');
    });

    test('15 位老证通过', () {
      expect(validateIdNumber('110101900101123'), isNull);
    });

    test('从号码取出生日期与性别', () {
      expect(birthDateFromIdNumber('110101199001011237'),
          DateTime(1990, 1, 1));
      expect(genderFromIdNumber('110101199001011237'), '男');
      // 第 17 位为偶数 -> 女。
      expect(genderFromIdNumber('110101199001012242'), '女');
    });
  });

  group('银行卡 Luhn 校验', () {
    test('合法卡号通过', () {
      expect(validateBankCardNumber(_icbc16), isNull);
    });

    test('Luhn 不通过', () {
      expect(validateBankCardNumber(_icbc16Fail), '卡号校验未通过（Luhn）');
    });

    test('长度：只接受 16、18、19 位（第 5c 条）', () {
      // 以下均为按 Luhn 算出的通用假卡号，与任何真实卡号无关。
      expect(validateBankCardNumber(_cmb16), isNull);
      expect(validateBankCardNumber(_cmb18), isNull);
      expect(validateBankCardNumber(_cmb19), isNull);
      expect(validateBankCardNumber(_len17),
          '卡号应为 16、18 或 19 位');
      expect(validateBankCardNumber('123456789012'), '卡号应为 16、18 或 19 位');
      expect(validateBankCardNumber(_icbc16Grouped), isNull);
    });

    test('BIN 识别银行', () {
      expect(bankNameFromBin(_icbc16), '中国工商银行');
      expect(bankNameFromBin(_cmbBin), '招商银行');
      expect(bankNameFromBin(_unknownBin), isNull);
    });
  });

  group('日期与性别民族校验', () {
    test('2 月 30 日不存在', () {
      expect(validateDateText('2026年2月30日'), '日期不存在或格式非法');
      expect(validateDateText('2026-02-29'), '日期不存在或格式非法');
      expect(validateDateText('2024-02-29'), isNull); // 闰年
      expect(validateDateText('2026年13月1日'), '日期不存在或格式非法');
    });

    test('性别只能是男/女', () {
      expect(validateGender('男'), isNull);
      expect(validateGender('女'), isNull);
      expect(validateGender('未知'), '性别应为男或女');
    });

    test('民族校验', () {
      expect(validateEthnicity('汉'), isNull);
      expect(validateEthnicity('维吾尔'), isNull);
      expect(validateEthnicity(''), '民族为空');
      expect(validateEthnicity('汉1'), '民族应为汉字');
    });

    test('护照号码校验', () {
      expect(validatePassportNumber('E12345678'), isNull);
      expect(validatePassportNumber('12345678'), '护照号码应同时包含字母与数字');
      expect(validatePassportNumber('E123'), '护照号码应为 8~9 位');
    });

    test('有效期限校验', () {
      expect(validatePeriodText('2016.01.01-2026.01.01'), isNull);
      expect(validatePeriodText('长期'), isNull);
      expect(validatePeriodText('2026.01.01-2016.01.01'), '有效期起止颠倒');
      expect(validatePeriodText('2026年2月30日-2027年1月1日'),
          '有效期限中的日期不存在或格式非法');
      expect(periodEndFromText('2016.01.01-2026.01.01'),
          DateTime(2026, 1, 1));
      expect(periodEndFromText('长期'), isNull);
    });

    test('月/年校验', () {
      expect(validateMonthYearText('09/28'), isNull);
      expect(validateMonthYearText('13/28'), '月份应在 1~12 之间');
      expect(validateMonthYearText('2028年9月'), isNull);
      expect(parseMonthYearText('09/28'), DateTime(2028, 9, 30));
    });
  });

  group('身份证解析', () {
    test('正面 + 背面完整解析', () {
      final parsed = parseOcr(
        'id_card',
        lines([
          '姓名张三',
          '性别男',
          '民族汉',
          '出生1990年1月1日',
          '住址北京市东城区东华门大街1号',
          '公民身份号码110101199001011237',
          '签发机关北京市公安局东城分局',
          '有效期限2016.01.01-2026.01.01',
        ]),
      );
      expect(parsed.valueOf('name'), '张三');
      expect(parsed.valueOf('id_number'), '110101199001011237');
      expect(parsed.valueOf('gender'), '男');
      expect(parsed.valueOf('ethnicity'), '汉');
      expect(parsed.valueOf('birth_date'), '1990-01-01');
      expect(parsed.valueOf('address'), '北京市东城区东华门大街1号');
      expect(parsed.valueOf('authority'), '北京市公安局东城分局');
      expect(parsed.valueOf('valid_period'), '2016.01.01-2026.01.01');
      expect(parsed.fields.every((f) => f.issue == null), isTrue);
    });

    test('校验码错误标出', () {
      final parsed = parseOcr(
        'id_card',
        lines(['公民身份号码110101199001011234']),
      );
      expect(parsed.field('id_number')?.issue, '校验码不正确');
    });

    test('出生日期与号码不一致标出', () {
      final parsed = parseOcr(
        'id_card',
        lines([
          '出生1991年5月5日',
          '公民身份号码110101199001011237',
        ]),
      );
      expect(parsed.field('birth_date')?.issue, '与身份证号内嵌日期不一致');
    });

    test('性别与号码奇偶不一致标出', () {
      final parsed = parseOcr(
        'id_card',
        lines([
          '性别女',
          '公民身份号码110101199001011237',
        ]),
      );
      expect(parsed.field('gender')?.issue, '与身份证号第 17 位奇偶不一致');
    });

    test('识别不到的字段留空，不编造', () {
      final parsed = parseOcr('id_card', lines(['姓名张三']));
      expect(parsed.valueOf('name'), '张三');
      expect(parsed.valueOf('id_number'), isNull);
      expect(parsed.rawText, contains('张三'));
    });

    test('低置信度字段也直接填入，不做区分标记', () {
      final parsed = parseOcr(
        'id_card',
        lines(['姓名张三'], confidence: 0.4),
      );
      // 识别结果直接填入字段，不再用“待确认”区分识别与手动输入；
      // 置信度只保留在数据里供正反面合并时取优。
      expect(parsed.valueOf('name'), '张三');
      expect(parsed.field('name')?.confidence, 0.4);
      expect(parsed.field('name')?.issue, isNull);
    });
  });

  group('护照解析', () {
    test('个人信息页完整解析', () {
      final parsed = parseOcr(
        'passport',
        lines([
          '姓名王小明',
          'WANG XIAOMING',
          '护照号码E12345678',
          '性别女',
          '出生日期1988年3月5日',
          '出生地点北京',
          '签发地点北京',
          '签发日期2018年4月1日',
          '有效期至2028年3月31日',
        ]),
      );
      expect(parsed.valueOf('name'), '王小明');
      expect(parsed.valueOf('name_pinyin'), 'WANG XIAOMING');
      expect(parsed.valueOf('passport_number'), 'E12345678');
      expect(parsed.valueOf('gender'), '女');
      expect(parsed.valueOf('birth_date'), '1988-03-05');
      expect(parsed.valueOf('birth_place'), '北京');
      expect(parsed.valueOf('issue_place'), '北京');
      // 有效期限是一个字段：签发日期 — 有效期至。
      expect(parsed.valueOf('valid_period'), '2018年04月01日 — 2028年03月31日');
      expect(parsed.valueOf('issue_date'), isNull);
      expect(parsed.valueOf('expiry_date'), isNull);
      expect(parsed.fields.every((f) => f.issue == null), isTrue);
    });
  });

  group('驾驶证解析', () {
    test('主页完整解析，证号做身份证校验', () {
      final parsed = parseOcr(
        'driver_license',
        lines([
          '姓名张三',
          '证号110101199001011237',
          '性别男',
          '出生日期1990年1月1日',
          '住址北京市东城区东华门大街1号',
          '准驾车型C1',
          '初次领证日期2010年5月20日',
          '有效期限2016.05.20-2026.05.20',
          '签发机关北京市公安局公安交通管理局',
        ]),
      );
      expect(parsed.valueOf('license_number'), '110101199001011237');
      expect(parsed.valueOf('vehicle_class'), 'C1');
      expect(parsed.valueOf('first_issue_date'), '2010-05-20');
      expect(parsed.field('license_number')?.issue, isNull);
    });
  });

  group('银行卡解析', () {
    test('卡号 + BIN 银行 + 有效期', () {
      final parsed = parseOcr(
        'bank_card',
        lines([
          '中国工商银行',
          _icbc16Grouped,
          'ZHANG SAN',
          '有效期 09/28',
        ]),
      );
      expect(parsed.valueOf('card_number'), _icbc16);
      expect(parsed.valueOf('bank_name'), '中国工商银行');
      expect(parsed.valueOf('holder_name'), 'ZHANG SAN');
      expect(parsed.valueOf('expiry_date'), '09/28');
      expect(parsed.field('card_number')?.issue, isNull);
    });

    test('无卡面文字时用 BIN 识别银行；BIN 对不上留空', () {
      final withBin = parseOcr(
        'bank_card',
        lines([_icbc16Grouped]),
      );
      expect(withBin.valueOf('bank_name'), '中国工商银行');
      final unknownBin = parseOcr(
        'bank_card',
        lines([_unknownGrouped]),
      );
      expect(unknownBin.valueOf('bank_name'), isNull);
    });

    test('Luhn 不通过标出', () {
      final parsed = parseOcr(
        'bank_card',
        lines([_icbc16FailGrouped]),
      );
      expect(parsed.field('card_number')?.issue, '卡号校验未通过（Luhn）');
    });

    test('卡号断成两行时拼接后解析（银色浮雕卡）', () {
      // Visa 测试号，与任何真实卡号无关。
      final parsed = parseOcr(
        'bank_card',
        lines([
          '中国银行',
          _visaFragA,
          _visaFragB,
          'VALID THRU 06/31',
        ]),
      );
      expect(parsed.valueOf('card_number'), _visaBase);
      expect(parsed.field('card_number')?.issue, isNull);
    });

    test('个别数字误读成易混字母时纠正后解析（银色浮雕卡）', () {
      // Visa 测试号，与任何真实卡号无关；末位 l 是数字 1 的误读。
      final parsed = parseOcr(
        'bank_card',
        lines(['中国银行', _visaMisread1]),
      );
      expect(parsed.valueOf('card_number'), _visaBase);
      expect(parsed.field('card_number')?.issue, isNull);
    });

    test('持卡人姓名不像名字时丢弃、不进字段（倒置误读的杂项，如“1”）', () {
      final parsed = parseOcr(
        'bank_card',
        lines(['中国工商银行', _icbc16Grouped, '持卡人 1']),
      );
      expect(parsed.valueOf('holder_name'), isNull);
    });

    test('持卡人姓名是拼音时保留', () {
      final parsed = parseOcr(
        'bank_card',
        lines(['中国工商银行', _icbc16Grouped, '持卡人 ZHANG SAN']),
      );
      expect(parsed.valueOf('holder_name'), 'ZHANG SAN');
    });
  });

  group('卡组织识别（第 1 条）', () {
    test('BIN 前缀识别各卡组织', () {
      expect(
          parseOcr('bank_card', lines([_unionpay16]))
              .valueOf('card_scheme'),
          '银联');
      expect(
          parseOcr('bank_card', lines([_visaBase]))
              .valueOf('card_scheme'),
          'Visa');
      expect(
          parseOcr('bank_card', lines([_mc51]))
              .valueOf('card_scheme'),
          '万事达');
      expect(
          parseOcr('bank_card', lines([_mc2221]))
              .valueOf('card_scheme'),
          '万事达');
      expect(
          parseOcr('bank_card', lines([_jcb]))
              .valueOf('card_scheme'),
          'JCB');
      expect(
          parseOcr('bank_card', lines([_amex]))
              .valueOf('card_scheme'),
          '美国运通');
      expect(
          parseOcr('bank_card', lines([_discover]))
              .valueOf('card_scheme'),
          'Discover');
    });

    test('BIN 对不上时用卡面标志文字', () {
      final visa = parseOcr(
        'bank_card',
        lines([_unknownGrouped, 'VISA']),
      );
      expect(visa.valueOf('card_scheme'), 'Visa');
      final unionpay = parseOcr(
        'bank_card',
        lines([_unknownGrouped, 'UnionPay']),
      );
      expect(unionpay.valueOf('card_scheme'), '银联');
    });

    test('两路不一致时以 BIN 为准', () {
      final parsed = parseOcr(
        'bank_card',
        lines([_visaBase, 'Mastercard']),
      );
      expect(parsed.valueOf('card_scheme'), 'Visa');
    });

    test('两路都认不到留空，不猜', () {
      final parsed = parseOcr(
        'bank_card',
        lines([_unknownGrouped]),
      );
      expect(parsed.valueOf('card_scheme'), isNull);
    });

    test('卡组织校验：只能是已知可选项', () {
      expect(validateCardScheme('银联'), isNull);
      expect(validateCardScheme('Visa'), isNull);
      expect(validateCardScheme('银联卡'), isNotNull);
    });
  });

  group('卡类识别（第 3 条）', () {
    test('借记/DEBIT/储蓄卡 → 储蓄卡；贷记/信用卡/CREDIT → 信用卡', () {
      expect(
          parseOcr('bank_card', lines(['借记卡', _icbc16Grouped]))
              .valueOf('card_type'),
          '储蓄卡');
      expect(
          parseOcr('bank_card', lines(['DEBIT', _icbc16Grouped]))
              .valueOf('card_type'),
          '储蓄卡');
      expect(
          parseOcr('bank_card', lines(['贷记卡', _icbc16Grouped]))
              .valueOf('card_type'),
          '信用卡');
      expect(
          parseOcr('bank_card', lines(['CREDIT', _icbc16Grouped]))
              .valueOf('card_type'),
          '信用卡');
    });

    test('认不到留空，不用 BIN 猜', () {
      final parsed = parseOcr(
        'bank_card',
        lines([_icbc16Grouped]),
      );
      expect(parsed.valueOf('card_type'), isNull);
    });

    test('卡类校验：只能是储蓄卡 / 信用卡', () {
      expect(validateCardType('储蓄卡'), isNull);
      expect(validateCardType('信用卡'), isNull);
      expect(validateCardType('借记卡'), isNotNull);
    });
  });

  group('安全码识别（第 2 条）', () {
    test('CVV 同行数字', () {
      final parsed = parseOcr(
        'bank_card',
        lines([_icbc16Grouped, 'CVV 123']),
      );
      expect(parsed.valueOf('security_code'), '123');
    });

    test('CVV 标签在上一行、数字在下一行', () {
      final parsed = parseOcr(
        'bank_card',
        lines([_icbc16Grouped, 'CVV', '456']),
      );
      expect(parsed.valueOf('security_code'), '456');
    });

    test('签名条“1234 567”取最后一段 3 位数', () {
      final parsed = parseOcr(
        'bank_card',
        lines([_icbc16Grouped, 'CVV 1234 567']),
      );
      expect(parsed.valueOf('security_code'), '567');
    });

    test('没有 CVV 标签留空', () {
      final parsed = parseOcr(
        'bank_card',
        lines([_icbc16Grouped]),
      );
      expect(parsed.valueOf('security_code'), isNull);
    });

    test('安全码校验：3 或 4 位数字', () {
      expect(validateSecurityCode('123'), isNull);
      expect(validateSecurityCode('1234'), isNull);
      expect(validateSecurityCode('12'), isNotNull);
      expect(validateSecurityCode('12345'), isNotNull);
      expect(validateSecurityCode('12a'), isNotNull);
    });

    test('无标签兜底：单独 3 位数字一行', () {
      final parsed = parseOcr('bank_card', lines(['123']));
      expect(parsed.valueOf('security_code'), '123');
    });

    test('无标签兜底：4 位 + 3 位取后 3 位（空格分隔）', () {
      final parsed = parseOcr('bank_card', lines(['1234 567']));
      expect(parsed.valueOf('security_code'), '567');
    });

    test('无标签兜底：4 位 + 3 位（连字符分隔）', () {
      final parsed = parseOcr('bank_card', lines(['1234-567']));
      expect(parsed.valueOf('security_code'), '567');
    });

    test('无标签兜底：4 位 + 3 位（连写 7 位）', () {
      final parsed = parseOcr('bank_card', lines(['1234567']));
      expect(parsed.valueOf('security_code'), '567');
    });

    test('无标签兜底：4+3 优先于单独 3 位', () {
      final parsed = parseOcr('bank_card', lines(['1234 567', '890']));
      expect(parsed.valueOf('security_code'), '567');
    });

    test('无标签兜底：电话号码与带字母的串不误认', () {
      final parsed = parseOcr(
        'bank_card',
        lines(['40066-95569', '+86-10-66086569', 'TKIZH14501/26 HiCo']),
      );
      expect(parsed.valueOf('security_code'), isNull);
    });

    test('无标签兜底：有卡号的正面不触发', () {
      final parsed = parseOcr(
        'bank_card',
        lines([_icbc16Grouped, '123']),
      );
      expect(parsed.valueOf('security_code'), isNull);
    });

    test('有 CVV 标签时标签路径优先于兜底', () {
      final parsed = parseOcr('bank_card', lines(['CVV 999', '123']));
      expect(parsed.valueOf('security_code'), '999');
    });
  });

  /// 中行长城环球通信用卡真机样本（v1.0.35“识别原文”，2026-12-01）：
  /// 卡号与持卡人姓名均为程序现算的假值（456351 为中行 Visa 白金卡
  /// BIN），反面安全码用 123 代替真机读数；置信度按原文照抄。
  /// 正面 10 行；反面取与安全码相关的行。
  List<OcrLine> bocFrontLines() => [
        OcrLine(text: '中國銀行', confidence: 0.50),
        OcrLine(text: 'BANK OF CHINA CREDIT', confidence: 0.50),
        OcrLine(text: 'CREDIT', confidence: 0.50, source: 'enhanced'),
        OcrLine(text: '长城环球通信用卡', confidence: 1.00),
        OcrLine(text: _bocVisa16Grouped, confidence: 0.30),
        OcrLine(text: 'MONTH/YEAR', confidence: 0.50),
        OcrLine(text: '06/31', confidence: 0.50),
        OcrLine(text: 'LI WEI', confidence: 0.30),
        OcrLine(text: 'VISA', confidence: 1.00, source: 'enhanced'),
        OcrLine(text: 'Platinum', confidence: 0.50),
      ];

  List<OcrLine> bocBackLines() => [
        OcrLine(text: 'TKIZH14501/26 HiCo', confidence: 1.00),
        // 真机反面这行是单独 3 位数字（安全码），此处用假值 123。
        OcrLine(text: '123', confidence: 1.00),
        OcrLine(text: 'AUTHONIZED SIGNATURE', confidence: 0.50),
        OcrLine(text: 'PPE8NA', confidence: 0.30),
        OcrLine(text: '中国银行信用卡贵宾服务专线', confidence: 1.00),
        OcrLine(text: '40066-95569', confidence: 1.00),
        OcrLine(text: '境外找打 +86-10-66086569', confidence: 0.30),
        OcrLine(text: '银行网站|Wwwidc.cn', confidence: 0.30),
        OcrLine(text: 'BOC', confidence: 0.30),
        OcrLine(text: 'G BANK OF CHINA', confidence: 0.50),
        OcrLine(text: 'REWARDS', confidence: 1.00),
      ];

  group('中行卡真机样本（v1.0.35 识别原文）', () {
    test('正面：低置信度卡号 0.30 也能认出，有效期 06/31 在', () {
      final parsed = parseOcr('bank_card', bocFrontLines());
      expect(parsed.valueOf('card_number'), _bocVisa16);
      expect(parsed.field('card_number')?.issue, isNull);
      expect(parsed.valueOf('expiry_date'), '06/31');
      expect(parsed.field('expiry_date')?.issue, isNull);
      expect(parsed.valueOf('bank_name'), '中国银行');
      expect(parsed.valueOf('card_scheme'), 'Visa');
      expect(parsed.valueOf('card_type'), '信用卡');
      expect(parsed.valueOf('holder_name'), 'LI WEI');
      // 正面有卡号，无标签兜底不触发，安全码留空。
      expect(parsed.valueOf('security_code'), isNull);
    });

    test('反面：无标签兜底填入安全码，电话与带字母串不误认', () {
      final parsed = parseOcr('bank_card', bocBackLines());
      expect(parsed.valueOf('security_code'), '123');
      expect(parsed.valueOf('card_number'), isNull);
      // 反面“AUTHONIZED SIGNATURE”是签名条标签行，不是持卡人：
      // 以前它会被拼音姓名正则匹配，合并时 0.50 置信度盖掉正面真名。
      expect(parsed.valueOf('holder_name'), isNull);
    });

    test('卡面标签行（VALID THRU / MEMBER SINCE / 签名条）不是持卡人', () {
      final parsed = parseOcr(
        'bank_card',
        lines([
          'VALID THRU',
          'MEMBER SINCE',
          'AUTHORIZED SIGNATURE',
          'EXPIRY DATE',
          'ZHANG SAN',
        ]),
      );
      expect(parsed.valueOf('holder_name'), 'ZHANG SAN');
      expect(
        parseOcr('bank_card', lines(['VALID THRU'])).valueOf('holder_name'),
        isNull,
      );
      expect(
        parseOcr('bank_card', lines(['MEMBER SINCE']))
            .valueOf('holder_name'),
        isNull,
      );
    });

    test('正反面合并：卡号、有效期、安全码都在，只在空字段填入', () {
      final front = parseOcr('bank_card', bocFrontLines());
      final back = parseOcr('bank_card', bocBackLines());
      final merged = mergeParsed(front, back);
      expect(merged.valueOf('card_number'), _bocVisa16);
      expect(merged.valueOf('expiry_date'), '06/31');
      expect(merged.valueOf('security_code'), '123');
      expect(merged.field('security_code')?.issue, isNull);
      // 正面真名 0.30 不能被反面签名条行 0.50 盖掉。
      expect(merged.valueOf('holder_name'), 'LI WEI');
    });
  });

  group('社保卡解析', () {
    test('姓名 + 社会保障号码 + 发卡日期 + 有效期', () {
      final parsed = parseOcr(
        'social_security',
        lines([
          '姓名张三',
          '社会保障号码110101199001011237',
          '发卡日期2020年1月10日',
          '有效期2020年01月至2030年01月',
          '发卡机构北京市社会保障卡服务中心',
        ]),
      );
      expect(parsed.valueOf('name'), '张三');
      expect(parsed.valueOf('social_number'), '110101199001011237');
      // 有效期限是一个字段：发卡日期 — 有效期（年月区间取截止月最后一天）。
      expect(parsed.valueOf('valid_period'), '2020年01月10日 — 2030年01月31日');
      expect(parsed.valueOf('issue_date'), isNull);
      expect(parsed.valueOf('expiry_date'), isNull);
      expect(parsed.field('social_number')?.issue, isNull);
    });
  });

  group('户口本解析', () {
    test('首页完整解析', () {
      final parsed = parseOcr(
        'household',
        lines([
          '户主姓名张大山',
          '户号123456789',
          '住址北京市朝阳区建国路1号',
          '签发机关北京市公安局朝阳分局',
          '签发日期2020年6月1日',
          '户别家庭户',
        ]),
      );
      expect(parsed.valueOf('holder_name'), '张大山');
      expect(parsed.valueOf('household_number'), '123456789');
      expect(parsed.valueOf('address'), '北京市朝阳区建国路1号');
      expect(parsed.valueOf('issue_date'), '2020-06-01');
      expect(parsed.valueOf('household_type'), '家庭户');
    });

    test('成员页提取姓名与关系', () {
      final parsed = parseOcr(
        'household',
        lines([
          '姓名张小山',
          '与户主关系之子',
        ]),
      );
      expect(parsed.valueOf('member_name'), '张小山');
      expect(parsed.valueOf('member_relation'), '之子');
    });
  });

  group('自定义类型通用解析', () {
    test('提取号码与日期，保留全文', () {
      final parsed = parseOcr(
        'custom_type_id',
        lines([
          '姓名张三',
          '编号 987654321',
          '2020年1月1日',
        ]),
      );
      expect(parsed.valueOf('name'), '张三');
      expect(parsed.valueOf('number'), '987654321');
      expect(parsed.valueOf('date'), '2020-01-01');
      expect(parsed.rawText, contains('编号'));
      expect(parsed.segments.length, 3);
    });
  });

  group('正反面合并与映射', () {
    test('mergeParsed 按置信度取优、字段取并集', () {
      final front = parseOcr(
        'id_card',
        lines(['姓名张三', '公民身份号码110101199001011237']),
      );
      final back = parseOcr(
        'id_card',
        lines(
          ['签发机关北京市公安局东城分局', '有效期限2016.01.01-2026.01.01'],
          confidence: 0.5,
        ),
      );
      final merged = mergeParsed(front, back);
      expect(merged.valueOf('name'), '张三');
      expect(merged.valueOf('authority'), '北京市公安局东城分局');
      expect(merged.valueOf('valid_period'), '2016.01.01-2026.01.01');
      expect(merged.field('authority')?.confidence, 0.5);
    });

    test('applyParsedToRecord 映射号码与到期日', () {
      final now = DateTime.now();
      final doc = DocumentRecord(
        id: '1',
        typeId: 'id_card',
        label: '身份证',
        createdAt: now,
        updatedAt: now,
      );
      final parsed = parseOcr(
        'id_card',
        lines([
          '姓名张三',
          '公民身份号码110101199001011237',
          '有效期限2016.01.01-2026.01.01',
        ]),
      );
      final applied = applyParsedToRecord(doc, parsed);
      expect(applied.number, '110101199001011237');
      expect(applied.expiryDate, DateTime(2026, 1, 1));
      expect(applied.fields['name'], '张三');
      expect(applied.ocrText, contains('张三'));
    });

    test('applyParsedToRecord 不覆盖手动已填的值', () {
      final now = DateTime.now();
      final doc = DocumentRecord(
        id: '1',
        typeId: 'bank_card',
        label: '银行卡',
        number: _icbc16,
        createdAt: now,
        updatedAt: now,
      );
      final parsed = parseOcr(
        'bank_card',
        lines([_cmb16Grouped, '有效期 09/28']),
      );
      final applied = applyParsedToRecord(doc, parsed);
      expect(applied.number, _icbc16);
      expect(applied.expiryDate, DateTime(2028, 9, 30));
    });

    test('applyParsedToRecord 不再往 label 里填姓名（第 3 条修订）', () {
      final now = DateTime.now();
      final doc = DocumentRecord(
        id: '1',
        typeId: 'id_card',
        label: '',
        createdAt: now,
        updatedAt: now,
      );
      final parsed = parseOcr(
        'id_card',
        lines(['姓名张三', '公民身份号码110101199001011237']),
      );
      final applied = applyParsedToRecord(doc, parsed);
      // label 原样透传（空就是空），姓名只进 fields，不再当证件名称。
      expect(applied.label, '');
      expect(applied.fields['name'], '张三');
    });

    test('applyParsedToRecord 已有名称时不被识别姓名覆盖', () {
      final now = DateTime.now();
      final doc = DocumentRecord(
        id: '1',
        typeId: 'id_card',
        label: '我的身份证',
        createdAt: now,
        updatedAt: now,
      );
      final parsed = parseOcr('id_card', lines(['姓名张三']));
      final applied = applyParsedToRecord(doc, parsed);
      expect(applied.label, '我的身份证');
    });

    test('applyParsedToRecord 有效期限起日作为签发日期', () {
      final now = DateTime.now();
      final doc = DocumentRecord(
        id: '1',
        typeId: 'passport',
        label: '',
        createdAt: now,
        updatedAt: now,
      );
      final parsed = parseOcr(
        'passport',
        lines(['姓名王小明', '签发日期2018年4月1日', '有效期至2028年3月31日']),
      );
      final applied = applyParsedToRecord(doc, parsed);
      expect(applied.label, '');
      expect(applied.issueDate, DateTime(2018, 4, 1));
      expect(applied.expiryDate, DateTime(2028, 3, 31));
    });

    test('applyParsedToRecord 银行卡持卡人姓名只进 fields，不当 label', () {
      final now = DateTime.now();
      final doc = DocumentRecord(
        id: '1',
        typeId: 'bank_card',
        label: '',
        createdAt: now,
        updatedAt: now,
      );
      final parsed = parseOcr(
        'bank_card',
        lines(['中国工商银行', _icbc16Grouped, 'ZHANG SAN']),
      );
      final applied = applyParsedToRecord(doc, parsed);
      expect(applied.label, '');
      expect(applied.fields['holder_name'], 'ZHANG SAN');
    });

    test('applyParsedToRecord label 原样透传，不受解析字段影响', () {
      final now = DateTime.now();
      final doc = DocumentRecord(
        id: '1',
        typeId: 'bank_card',
        label: '',
        createdAt: now,
        updatedAt: now,
      );
      // 直接构造带 issue 的 holder_name 字段：label 仍原样透传，
      // 字段本身照常进 fields（校验问题由界面标橙，用户核对）。
      final parsed = ParsedDocument(
        typeKey: 'bank_card',
        fields: [
          ParsedField(key: 'card_number', label: '卡号', value: _icbc16),
          ParsedField(
            key: 'holder_name',
            label: '持卡人姓名',
            value: '1',
            issue: '姓名格式不正确',
          ),
        ],
        rawText: '',
      );
      final applied = applyParsedToRecord(doc, parsed);
      expect(applied.label, '');
      expect(applied.fields['holder_name'], '1');
    });
  });

  group('有效期限（一个字段）', () {
    test('只认出一边也算有效，不算事实性错误', () {
      expect(validatePeriodText('2028年03月31日'), isNull);
      expect(validatePeriodText('2018年04月01日 — '), isNull);
      expect(validatePeriodText('长期'), isNull);
      expect(validatePeriodText('2018年04月01日 — 长期'), isNull);
    });

    test('起止颠倒与非法日期仍标出', () {
      expect(validatePeriodText('2028年03月31日 — 2018年04月01日'),
          '有效期起止颠倒');
      expect(validatePeriodText('2018年13月01日 — 2028年03月31日'),
          '有效期限中的日期不存在或格式非法');
    });

    test('formatPeriodText 按缺边情况序列化', () {
      expect(
        formatPeriodText(DateTime(2018, 4, 1), DateTime(2028, 3, 31)),
        '2018年04月01日 — 2028年03月31日',
      );
      expect(
        formatPeriodText(DateTime(2018, 4, 1), null),
        '2018年04月01日 —',
      );
      expect(
        formatPeriodText(null, DateTime(2028, 3, 31)),
        '2028年03月31日',
      );
      expect(formatPeriodText(null, null), '');
    });

    test('护照只认出签发日期时期限只含起始', () {
      final parsed = parseOcr(
        'passport',
        lines(['姓名王小明', '签发日期2018年4月1日']),
      );
      expect(parsed.valueOf('valid_period'), '2018年04月01日 —');
      expect(parsed.field('valid_period')?.issue, isNull);
    });
  });

  group('智能填入去脏数据', () {
    test('签发机关重复前缀被剥离', () {
      final parsed = parseOcr(
        'id_card',
        lines(['签发机关：签发机关北京市公安局东城分局']),
      );
      expect(parsed.valueOf('authority'), '北京市公安局东城分局');
    });

    test('姓名含乱码字符时乱码被去掉', () {
      final parsed = parseOcr(
        'id_card',
        lines(['姓名张�三']),
      );
      expect(parsed.valueOf('name'), '张三');
      expect(parsed.field('name')?.issue, isNull);
    });
  });

  group('日期跨行识别', () {
    test('出生日期拆成两行能拼回', () {
      final parsed = parseOcr(
        'id_card',
        lines(['出生1990年5月', '12日']),
      );
      expect(parsed.valueOf('birth_date'), '1990-05-12');
    });

    test('带空格的日期能解析', () {
      final parsed = parseOcr(
        'id_card',
        lines(['出生 1990 年 5 月 12 日']),
      );
      expect(parsed.valueOf('birth_date'), '1990-05-12');
    });

    test('有效期限拆成两行能拼回，格式保持原样', () {
      final parsed = parseOcr(
        'id_card',
        lines(['有效期限2016.01.01-', '2026.01.01']),
      );
      expect(parsed.valueOf('valid_period'), '2016.01.01-2026.01.01');
    });
  });

  group('地址跨行识别', () {
    test('住址拆成两行拼成完整地址', () {
      final parsed = parseOcr(
        'id_card',
        lines(['住址北京市东城区东华门', '大街1号']),
      );
      expect(parsed.valueOf('address'), '北京市东城区东华门大街1号');
    });

    test('下一行是公民身份号码时不被误拼', () {
      final parsed = parseOcr(
        'id_card',
        lines([
          '住址北京市东城区东华门',
          '大街1号',
          '公民身份号码110101199001011237',
        ]),
      );
      expect(parsed.valueOf('address'), '北京市东城区东华门大街1号');
      expect(parsed.valueOf('id_number'), '110101199001011237');
    });

    test('住址后紧跟字段标签行时不续拼', () {
      final parsed = parseOcr(
        'id_card',
        lines(['住址北京市', '公民身份号码110101199001011237']),
      );
      expect(parsed.valueOf('address'), '北京市');
    });
  });

  group('证件类型自动识别', () {
    test('身份证', () {
      expect(
        detectDocumentType([
          '姓名张三',
          '性别男',
          '民族汉',
          '出生1990年1月1日',
          '住址北京市东城区东华门大街1号',
          '公民身份号码110101199001011237',
          '签发机关北京市公安局东城分局',
          '有效期限2016.01.01-2026.01.01',
        ]),
        'id_card',
      );
    });

    test('护照', () {
      expect(
        detectDocumentType([
          '姓名王小明',
          'WANG XIAOMING',
          '护照号码E12345678',
          '性别女',
          '出生日期1988年3月5日',
          '出生地点北京',
          '签发地点北京',
          '签发日期2018年4月1日',
          '有效期至2028年3月31日',
        ]),
        'passport',
      );
    });

    test('驾驶证', () {
      expect(
        detectDocumentType([
          '姓名张三',
          '证号110101199001011237',
          '性别男',
          '出生日期1990年1月1日',
          '住址北京市东城区东华门大街1号',
          '准驾车型C1',
          '初次领证日期2010年5月20日',
          '有效期限2016.05.20-2026.05.20',
          '签发机关北京市公安局公安交通管理局',
        ]),
        'driver_license',
      );
    });

    test('银行卡', () {
      expect(
        detectDocumentType([
          '中国工商银行',
          _icbc16Grouped,
          'ZHANG SAN',
          '有效期 09/28',
        ]),
        'bank_card',
      );
    });

    test('社保卡', () {
      expect(
        detectDocumentType([
          '姓名张三',
          '社会保障号码110101199001011237',
          '发卡日期2020年1月10日',
          '有效期2020年01月至2030年01月',
          '发卡机构北京市社会保障卡服务中心',
        ]),
        'social_security',
      );
    });

    test('户口本', () {
      expect(
        detectDocumentType([
          '户主姓名张大山',
          '户号123456789',
          '住址北京市朝阳区建国路1号',
          '签发机关北京市公安局朝阳分局',
          '签发日期2020年6月1日',
          '户别家庭户',
        ]),
        'household',
      );
    });

    test('模糊输入无法判断返回 null', () {
      expect(detectDocumentType(['姓名张三']), isNull);
      expect(detectDocumentType([]), isNull);
    });
  });

  group('姓名多层兜底（第 2 条反馈）', () {
    OcrLine boxLine(String text, double x, double y, double w, double h) =>
        OcrLine(text: text, confidence: 0.9, x: x, y: y, width: w, height: h);

    test('标签独占一行、名字在下一行', () {
      final parsed = parseOcr(
        'id_card',
        lines([
          '姓名',
          '张三',
          '性别男',
          '民族汉',
          '公民身份号码110101199001011237',
        ]),
      );
      expect(parsed.valueOf('name'), '张三');
    });

    test('名字独占一行、没有姓名标签', () {
      final parsed = parseOcr(
        'id_card',
        lines([
          '张三',
          '性别男',
          '民族汉',
          '出生1990年1月1日',
          '公民身份号码110101199001011237',
        ]),
      );
      expect(parsed.valueOf('name'), '张三');
    });

    test('名字中间带空格', () {
      final parsed = parseOcr(
        'id_card',
        lines(['姓名张 三', '公民身份号码110101199001011237']),
      );
      expect(parsed.valueOf('name'), '张三');
    });

    test('标签与名字之间插空格', () {
      final parsed = parseOcr(
        'id_card',
        lines(['姓 名 张 三', '性别男', '公民身份号码110101199001011237']),
      );
      expect(parsed.valueOf('name'), '张三');
    });

    test('名字后紧跟下一字段标签时截断', () {
      final parsed = parseOcr(
        'id_card',
        lines(['姓名张三性别男', '公民身份号码110101199001011237']),
      );
      expect(parsed.valueOf('name'), '张三');
    });

    test('包围盒：名字在标签同行右侧', () {
      final parsed = parseOcr(
        'id_card',
        [
          boxLine('姓名', 0.1, 0.8, 0.1, 0.05),
          boxLine('性别男', 0.1, 0.7, 0.1, 0.05),
          boxLine('民族汉', 0.3, 0.7, 0.1, 0.05),
          boxLine('张三', 0.25, 0.8, 0.1, 0.05),
          boxLine('公民身份号码110101199001011237', 0.1, 0.5, 0.6, 0.05),
        ],
      );
      expect(parsed.valueOf('name'), '张三');
    });

    test('没有姓名时不编造', () {
      final parsed = parseOcr(
        'id_card',
        lines(['性别男', '民族汉', '公民身份号码110101199001011237']),
      );
      expect(parsed.valueOf('name'), isNull);
    });
  });

  group('地址无空格（第 2 条反馈）', () {
    test('行内空格全部去掉', () {
      final parsed = parseOcr(
        'id_card',
        lines([
          '姓名张三',
          '住址北京市 东城区 东华门 大街1号',
          '公民身份号码110101199001011237',
        ]),
      );
      expect(parsed.valueOf('address'), '北京市东城区东华门大街1号');
    });

    test('跨行拼接时空格全部去掉', () {
      final parsed = parseOcr(
        'id_card',
        lines([
          '住址北京市 东城区',
          '东华门 大街 1 号',
          '公民身份号码110101199001011237',
        ]),
      );
      expect(parsed.valueOf('address'), '北京市东城区东华门大街1号');
    });
  });

  group('银行卡多路汇总选号（第 5b 条）', () {
    // 以下均为按 Luhn 算出的通用假卡号，与任何真实卡号无关。
    // 19 位 BIN+Luhn 双过（现算，62 开头）
    // 19 位仅 Luhn 通过（61 开头，BIN 未知，现算）
    // 19 位 BIN 已知但 Luhn 不通过（现算，末位改过）
    test('BIN+Luhn 双过者胜过仅 Luhn 通过的候选', () {
      final best = pickBestBankCardNumber([
        lines([_unknown19], confidence: 0.9),
        lines([_cmb19], confidence: 0.6),
      ]);
      expect(best?.value, _cmb19);
    });

    test('仅 Luhn 通过胜过 BIN 已知但 Luhn 不过的候选', () {
      final best = pickBestBankCardNumber([
        lines([_cmb19Fail], confidence: 0.9),
        lines([_unknown19], confidence: 0.6),
      ]);
      expect(best?.value, _unknown19);
    });

    test('17 位等非 16/18/19 位数字串不算卡号', () {
      final best = pickBestBankCardNumber([
        lines([_len17], confidence: 0.9),
      ]);
      expect(best, isNull);
    });

    test('卡号被断成两行时拼接（银色浮雕卡）', () {
      // Visa 测试号，与任何真实卡号无关。
      final best = pickBestBankCardNumber([
        lines([_visaFragA, _visaFragB], confidence: 0.9),
      ]);
      expect(best?.value, _visaBase);
    });

    test('个别数字读成易混字母时纠正后过 Luhn 才收', () {
      // Visa 测试号，与任何真实卡号无关；末位 l 是数字 1 的误读。
      final best = pickBestBankCardNumber([
        lines([_visaMisread1], confidence: 0.9),
      ]);
      expect(best?.value, _visaBase);
    });

    test('纠错超过 2 个字符时不收（不猜号）', () {
      final best = pickBestBankCardNumber([
        lines([_visaMisread3], confidence: 0.9),
      ]);
      expect(best, isNull);
    });

    test('带符号的行不参与拼接', () {
      // 下行带有效期符号，不是纯数字行，不拼。
      final best = pickBestBankCardNumber([
        lines([_visaFragA, '$_visaFragB 06/31'], confidence: 0.9),
      ]);
      expect(best, isNull);
    });

    test('解析时汇总各路试认行选号，不只取最好的一路', () {
      final parsed = parseOcr(
        'bank_card',
        lines(['中国工商银行', _unknown19]),
        extraAttempts: [
          lines([_cmb19], confidence: 0.6),
        ],
      );
      expect(parsed.valueOf('card_number'), _cmb19);
      expect(parsed.field('card_number')?.issue, isNull);
    });
  });

  group('银行卡名与持卡人（第 3 条修订前置修复）', () {
    test('招商银行不加“中国”前缀', () {
      final parsed = parseOcr(
        'bank_card',
        lines(['招商银行', _cmb16, 'ZHANG SAN']),
      );
      expect(parsed.valueOf('bank_name'), '招商银行');
    });

    test('中国银行不拼成“中国中国银行”', () {
      final parsed = parseOcr(
        'bank_card',
        lines(['中国银行', _bocBin, 'ZHANG SAN']),
      );
      expect(parsed.valueOf('bank_name'), '中国银行');
    });

    test('银行英文缩写不当持卡人姓名', () {
      final parsed = parseOcr(
        'bank_card',
        lines(['中国工商银行', _icbc16, 'ICBC']),
      );
      expect(parsed.valueOf('holder_name'), isNull);
      expect(parsed.valueOf('bank_name'), '中国工商银行');
    });
  });

  group('合并后按最终值重算校验（第 5a 条）', () {
    test('旧候选串的 Luhn issue 不带到合并后的正确号码上', () {
      final stale = parseOcr(
        'bank_card',
        lines([_icbc16Fail]),
      );
      expect(stale.field('card_number')?.issue, '卡号校验未通过（Luhn）');
      final fixed = parseOcr(
        'bank_card',
        lines([_icbc16], confidence: 0.95),
      );
      final merged = mergeParsed(stale, fixed);
      expect(merged.valueOf('card_number'), _icbc16);
      expect(merged.field('card_number')?.issue, isNull);
    });

    test('合并后仍不通过的号码保留 issue', () {
      final a = parseOcr(
        'bank_card',
        lines([_icbc16Fail]),
      );
      final b = parseOcr(
        'bank_card',
        lines([_icbc16Fail]),
      );
      final merged = mergeParsed(a, b);
      expect(merged.field('card_number')?.issue, '卡号校验未通过（Luhn）');
    });
  });

  group('证件类型自动识别：银行卡弱信号（第 2 条）', () {
    test('银行名 + 长数字串（Luhn 不过）+ VALID THRU 即判银行卡', () {
      expect(
        detectDocumentType([
          '中国工商银行',
          _cmb19Fail,
          'VALID THRU 09/28',
        ]),
        'bank_card',
      );
    });

    test('只有银行名不够判银行卡', () {
      expect(detectDocumentType(['中国工商银行']), isNull);
    });

    test('只有印字、没有卡号时，银行名 + 信用卡 + VISA 即判银行卡', () {
      // 银色浮雕卡：卡号读不到、 CREDIT 小字漏读时，剩下的印字信号
      // 也要过 30 分门槛，不再 fallback 回身份证。
      expect(
        detectDocumentType([
          '中国银行',
          '长城环球通信用卡',
          'VISA Platinum',
          'ZHANG SAN',
        ]),
        'bank_card',
      );
    });

    test('银行名带空格也算（Vision 常在汉字间插空格）', () {
      expect(detectDocumentType(['中国 银行', 'CREDIT']), 'bank_card');
    });

    test('VALID THRU 与日期分行时有效期也算', () {
      expect(
        detectDocumentType(['中国银行', 'VALID THRU', '06/31']),
        'bank_card',
      );
    });

    test('只有信用卡 + VISA、没有银行名/卡号/有效期时仍无法判断', () {
      expect(
        detectDocumentType(['长城环球通信用卡', 'VISA Platinum']),
        isNull,
      );
    });
  });

  group('保险解析（第 7 条）', () {
    // 通用假数据：示例公司名、张三、测试车牌，不含任何真实信息。
    List<OcrLine> carPolicyLines() => lines([
          '保单名称机动车交通事故责任强制保险',
          '保险单号PD202600000001',
          '保险人示例财产保险股份有限公司',
          '被保险人张三',
          '公民身份号码110101199001011237',
          '车牌号京A12345',
          '保险期间2026年01月01日零时起 至 2027年01月01日二十四时止',
          '保险费1234.56元',
        ]);

    test('车险：保单名称/保险方/被保险方/保险期/保险费/车牌都认出', () {
      final parsed = parseOcr('insurance', carPolicyLines());
      expect(parsed.valueOf('policy_name'), '机动车交通事故责任强制保险');
      expect(parsed.valueOf('insurer'), '示例财产保险股份有限公司');
      expect(parsed.valueOf('insured'), '张三');
      expect(parsed.valueOf('insurance_period'),
          '2026年01月01日 — 2027年01月01日');
      expect(parsed.valueOf('premium'), '1234.56元');
      expect(parsed.valueOf('plate_number'), '京A12345');
      expect(parsed.field('insurance_period')?.issue, isNull);
      expect(parsed.field('plate_number')?.issue, isNull);
    });

    test('保险方不取成被保险人：公司名正则兜底', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '示例财产保险股份有限公司',
          '被保险人张三',
          '保险期间2026年1月1日 至 2027年1月1日',
        ]),
      );
      expect(parsed.valueOf('insurer'), '示例财产保险股份有限公司');
      expect(parsed.valueOf('insured'), '张三');
    });

    test('非车险不产出车牌字段', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '保单名称示例健康保险',
          '保险人示例人寿保险股份有限公司',
          '被保险人张三',
          '保险期间2026年1月1日 至 2027年1月1日',
          '保险费500.00元',
        ]),
      );
      expect(parsed.valueOf('policy_name'), '示例健康保险');
      expect(parsed.valueOf('premium'), '500.00元');
      expect(parsed.field('plate_number'), isNull);
    });

    test('保险期拆行：“自起始日起 / 至截止日止”跨行拼回', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '保单名称机动车交通事故责任强制保险',
          '保险期间自2026年1月1日起',
          '至2027年1月1日止',
          '车牌号京A12345',
        ]),
      );
      expect(parsed.valueOf('insurance_period'),
          '2026年01月01日 — 2027年01月01日');
    });

    test('保险金额是保额、不当保费', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '保单名称示例健康保险',
          '保险金额100000.00元',
          '保险费500.00元',
        ]),
      );
      expect(parsed.valueOf('premium'), '500.00元');
    });

    test('保险期截止日接进到期提醒（expiryDate/issueDate）', () {
      final now = DateTime.now();
      final doc = DocumentRecord(
        id: '1',
        typeId: 'insurance',
        label: '保险',
        createdAt: now,
        updatedAt: now,
      );
      final parsed = parseOcr('insurance', carPolicyLines());
      final applied = applyParsedToRecord(doc, parsed);
      expect(applied.expiryDate, DateTime(2027, 1, 1));
      expect(applied.issueDate, DateTime(2026, 1, 1));
      expect(applied.fields['policy_name'], '机动车交通事故责任强制保险');
      // 保险单号接进证件号码（doc.number）。
      expect(applied.number, '202600000001');
      expect(applied.fields['policy_number'], '202600000001');
    });

    test('periodFieldKey：保险是 insurance_period，其余沿用 valid_period', () {
      expect(periodFieldKey('insurance'), 'insurance_period');
      expect(periodFieldKey('id_card'), 'valid_period');
      expect(periodFieldKey('bank_card'), isNull);
      expect(periodFieldKey('household'), isNull);
    });

    test('第 10 条：机动车商业保险电子保单——标题/跨行公司名/拆行被保险人/带时分保险期', () {
      // 按机动车商业保险电子保单的版式构造的假值 OCR 行：
      // 标题行、鉴于条款、被保险人表格行拆成独占行、保险期间
      // “自…00时00分起 至…24时00分止”、重要提示条款干扰行、
      // 保险人栏公司名称跨行断开。全部为通用假值。
      // 注：“交付保 险费”里的空格模拟 Vision 在词间插入的空格，
      // 真实识别中保费仍能正确命中“保险费合计”行。
      final parsed = parseOcr(
        'insurance',
        lines([
          '国家金融监督管理总局监制',
          '机动车商业保险保险单（电子保单）',
          '鉴于投保人已向保险人提出投保申请，并同意按约定交付保 险费，保险人依照承保险种及其对应条款和特别约定承担赔偿责任。',
          '被保险人',
          '姓名/名称 李四',
          '证件号码 110101199001011237',
          '住所 示例省示例市示例区示例路1号',
          '号牌号码 京B12345',
          '保险费合计（人民币大写）： 贰仟捌佰玖拾元壹角伍分 （¥： 2890.15 元）',
          '保险期间',
          '自 2026年03月01日00时00分 起 至 2027年02月28日24时00分 止',
          '3. 请详细阅读承保险种对应的保险条款，特别是责任免除、投保人、被保险人义务、赔偿处理和通用条款等。',
          '保险人',
          '公司名称： 示例财产保险股份有限公司杭',
          '州分公司',
          '公司地址： 示例省杭州市示例区示例路2号',
          '签单日期： 2026年01月21日',
        ]),
      );
      expect(parsed.valueOf('policy_name'), '机动车商业保险保险单（电子保单）');
      expect(parsed.valueOf('insurer'), '示例财产保险股份有限公司杭州分公司');
      expect(parsed.valueOf('insured'), '李四');
      expect(parsed.valueOf('insurance_period'),
          '2026年03月01日 — 2027年02月28日');
      expect(parsed.field('insurance_period')?.issue, isNull);
      expect(parsed.valueOf('premium'), '2890.15元');
      expect(parsed.valueOf('plate_number'), '京B12345');
    });

    test('第 10 条：保险人栏公司名不跨行时直接取，条款句不干扰', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '机动车商业保险保险单（电子保单）',
          '鉴于投保人已向保险人提出投保申请，并同意按约定交付保 险费，保险人依照承保险种及其对应条款和特别约定承担赔偿责任。',
          '被保险人张三',
          '保险人',
          '公司名称： 示例人寿保险股份有限公司',
          '公司地址： 示例省示例市示例路3号',
          '保险期间2026年1月1日 至 2027年1月1日',
        ]),
      );
      expect(parsed.valueOf('policy_name'), '机动车商业保险保险单（电子保单）');
      expect(parsed.valueOf('insurer'), '示例人寿保险股份有限公司');
      expect(parsed.valueOf('insured'), '张三');
    });

    test('第 10 条：被保险人行合并成一行时取姓名/名称后的名字', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '被保险人 姓名/名称 王五 证件号码 110101199001011237',
          '保险期间2026年1月1日 至 2027年1月1日',
        ]),
      );
      expect(parsed.valueOf('insured'), '王五');
    });

    test('第 10 条：被保险方是单位时取全名', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '被保险人',
          '姓名/名称 示例科技有限公司',
          '保险期间2026年1月1日 至 2027年1月1日',
        ]),
      );
      expect(parsed.valueOf('insured'), '示例科技有限公司');
    });

    test('第 6 条 v1.0.21：姓名/名称行在标签行上方时仍取到名字', () {
      // 实测保单版式：姓名/名称行在表格首行、“被保险人”标签垂直居中，
      // Vision 先出姓名行、后出标签行；住所、联系方式行在标签行下方。
      final parsed = parseOcr(
        'insurance',
        lines([
          '机动车商业保险保险单（电子保单）',
          '鉴于投保人已向保险人提出投保申请，并同意按约定交付保险费，保险人依照承保险种及其对应条款和特别约定承担赔偿责任。',
          '姓名/名称 王五',
          '证件号码 110101199001011237',
          '被保险人',
          '住所 示例省示例市示例区示例路1号',
          '联系方式 13800000000',
          '号牌号码 京C12345',
          '保险期间2026年01月01日零时起 至 2027年01月01日二十四时止',
          '保险费3778.26元',
        ]),
      );
      expect(parsed.valueOf('insured'), '王五');
      expect(parsed.valueOf('plate_number'), '京C12345');
      // 注：条款行“交付保险费”曾先命中让 _findPremium 落空
      // （v1.0.18 遗留）；现 _findPremium 跳过条款句，保费取到。
      expect(parsed.valueOf('premium'), '3778.26元');
    });

    test('第 6 条 v1.0.21：独占一行的“住所”标签不当被保险方', () {
      // Vision 把“住所”行拆成标签与值两行时，标签行不得当成姓名。
      final parsed = parseOcr(
        'insurance',
        lines([
          '机动车商业保险保险单（电子保单）',
          '被保险人',
          '住所',
          '示例省示例市示例区示例路1号',
          '姓名/名称 赵六',
          '证件号码 110101199001011237',
          '保险期间2026年1月1日 至 2027年1月1日',
        ]),
      );
      expect(parsed.valueOf('insured'), '赵六');
    });

    test('第 6 条 v1.0.21：只有字段标签、没有姓名时留空、不猜', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '机动车商业保险保险单（电子保单）',
          '被保险人',
          '住所',
          '示例省示例市示例区示例路1号',
          '保险期间2026年1月1日 至 2027年1月1日',
          '保险费500.00元',
        ]),
      );
      expect(parsed.valueOf('insured'), isNull);
      expect(parsed.valueOf('premium'), '500.00元');
    });

    test('第 6 条 v1.0.21：姓名/名称行的值是字段标签时留空', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '机动车商业保险保险单（电子保单）',
          '被保险人',
          '姓名/名称 住所',
          '保险期间2026年1月1日 至 2027年1月1日',
          '保险费500.00元',
        ]),
      );
      expect(parsed.valueOf('insured'), isNull);
    });

    test('第 10 条：保险期间单行“自…00时00分起 至…24时00分止”', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '保险期间 自 2026年03月01日00时00分 起 至 2027年02月28日24时00分 止',
          '车牌号京B12345',
        ]),
      );
      expect(parsed.valueOf('insurance_period'),
          '2026年03月01日 — 2027年02月28日');
      expect(parsed.field('insurance_period')?.issue, isNull);
    });

    test('第 10 条：只有条款句时保险方与被保险方留空，不编造', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '鉴于投保人已向保险人提出投保申请，并同意按约定交付保险费，保险人依照承保险种及其对应条款和特别约定承担赔偿责任。',
          '3. 请详细阅读承保险种对应的保险条款，特别是责任免除、投保人、被保险人义务、赔偿处理和通用条款等。',
          '5. 被保险人应当在保险事故发生后及时通知保险人。',
          '保险期间2026年1月1日 至 2027年1月1日',
        ]),
      );
      expect(parsed.field('insurer'), isNull);
      expect(parsed.field('insured'), isNull);
    });

    test('第 10 条：标题行不带（电子保单）时也取；保险单号不被当标题', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '机动车交通事故责任强制保险单',
          '保险单号PD202600000001',
          '保险期间2026年1月1日 至 2027年1月1日',
        ]),
      );
      expect(parsed.valueOf('policy_name'), '机动车交通事故责任强制保险单');
    });

    test('交强险拆行：保险费合计拆三行、公司名断在地址行后，两栏都取到', () {
      // 按交强险电子保单的表格拆行版式构造的假值 OCR 行：
      // 保险费合计行拆成“标签 / 中文大写 / （¥：数字）其中救助基金”，
      // 公司名中途断开、地址行插在两半之间。
      final parsed = parseOcr(
        'insurance',
        lines([
          '机动车交通事故责任强制保险单（电子保单）',
          '保险单号AB202600000002',
          '被保险人李四',
          '号牌号码京A12345',
          '保险费合计（人民币大写）：',
          '壹仟贰佰叁拾肆元伍角陆分',
          '（¥：1234.56元）其中救助基金（2%）¥：24.69元',
          '保险期间自2026年03月01日00时00分起至2027年02月28日24时00分止',
          '1、本合同的保险费为1234元，其中不含税价格为1164.15元，增值税额为70.41元。',
          '公司名称：安平财产保险股份有限公 公司地址：浙江省杭州市西湖区文三路123号',
          '司西湖支公司',
          '客服/投诉热线：95519',
        ]),
      );
      expect(parsed.valueOf('insurer'), '安平财产保险股份有限公司西湖支公司');
      expect(parsed.valueOf('premium'), '1234.56元');
      expect(parsed.valueOf('insured'), '李四');
      expect(parsed.valueOf('plate_number'), '京A12345');
      expect(parsed.valueOf('insurance_period'),
          '2026年03月01日 — 2027年02月28日');
    });

    test('保险方：标签独占一行、公司名中途断开时拼全', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '机动车交通事故责任强制保险单（电子保单）',
          '被保险人李四',
          '保险期间自2026年03月01日00时00分起至2027年02月28日24时00分止',
          '公司名称：',
          '安平财产保险股份有限公 公司地址：浙江省杭州市西湖区文三路123号',
          '司西湖支公司',
        ]),
      );
      expect(parsed.valueOf('insurer'), '安平财产保险股份有限公司西湖支公司');
    });

    test('保险方：公司名断在地址行前、支公司在地址行后', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '机动车交通事故责任强制保险单（电子保单）',
          '被保险人李四',
          '公司名称：安平财产保险股份有限公',
          '公司地址：浙江省杭州市西湖区文三路123号',
          '司西湖支公司',
          '客服/投诉热线：95519',
        ]),
      );
      expect(parsed.valueOf('insurer'), '安平财产保险股份有限公司西湖支公司');
    });

    test('保险方：公司名带空格时正则兜底', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '机动车交通事故责任强制保险单（电子保单）',
          '被保险人李四',
          '安平财产保险 股份有限公司',
          '保险期间2026年3月1日 至 2027年2月28日',
        ]),
      );
      expect(parsed.valueOf('insurer'), '安平财产保险股份有限公司');
    });

    test('保费：总保险费独占一行、金额在下一行', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '机动车交通事故责任强制保险单（电子保单）',
          '被保险人李四',
          '总保险费',
          '1234.56元',
        ]),
      );
      expect(parsed.valueOf('premium'), '1234.56元');
    });

    test('保费：交付保险费条款句在前、总保险费在后', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '机动车交通事故责任强制保险单（电子保单）',
          '被保险人李四',
          '投保人应按期交付保险费，逾期未付的保险人有权解除合同。',
          '总保险费： 665.00元',
        ]),
      );
      expect(parsed.valueOf('premium'), '665.00元');
    });

    test('保费：金额行后的救助基金百分比不当保费', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '机动车交通事故责任强制保险单（电子保单）',
          '被保险人李四',
          '保险费合计（人民币大写）：壹仟贰佰叁拾肆元伍角陆分（¥：1234.56元）其中救助基金（2%）¥：24.69元',
        ]),
      );
      expect(parsed.valueOf('premium'), '1234.56元');
    });

    test('保费：只有救助基金金额时留空、不把救助基金当保费', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '机动车交通事故责任强制保险单（电子保单）',
          '被保险人李四',
          '总保险费',
          '其中救助基金（2%）¥：13.30元',
        ]),
      );
      expect(parsed.field('premium'), isNull);
    });

    test('被保险方：条款名称表头不当被保险方，取到真名', () {
      // 驾乘险页版式：被保险人标签后 3 行内出现承保险种表的
      // “条款名称”栏头，真实人名在姓名/名称行。
      final parsed = parseOcr(
        'insurance',
        lines([
          '机动车交通事故责任强制保险单（电子保单）',
          '被保险人',
          '条款名称',
          '姓名/名称 李四',
          '保险期间2026年3月1日 至 2027年2月28日',
          '号牌号码京A12345',
        ]),
      );
      expect(parsed.valueOf('insured'), '李四');
    });

    test('被保险方：只有条款名称表头、没有姓名时留空', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '机动车交通事故责任强制保险单（电子保单）',
          '被保险人',
          '条款名称',
          '保险期间2026年3月1日 至 2027年2月28日',
        ]),
      );
      expect(parsed.field('insured'), isNull);
    });
  });

  group('保险单号存入证件号码', () {
    // 全部用虚构数字串，不含任何真实信息。
    test('“保险单号”标签后的 22 位纯数字进 policy_number，且无校验问题', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '机动车交通事故责任强制保险单（电子保单）',
          '保险单号： 1234567890123456789012',
          '被保险人张三',
          '保险期间2026年1月1日 至 2027年1月1日',
        ]),
      );
      expect(parsed.valueOf('policy_number'), '1234567890123456789012');
      expect(parsed.field('policy_number')?.issue, isNull);
    });

    test('“保单号”标签也认；数字带空格时去空格后取', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '机动车商业保险保险单（电子保单）',
          '保单号： 1234 5678 9012 3456 7890 12',
          '被保险人张三',
        ]),
      );
      expect(parsed.valueOf('policy_number'), '1234567890123456789012');
    });

    test('applyParsedToRecord：保单号接进 doc.number', () {
      final now = DateTime.now();
      final doc = DocumentRecord(
        id: '1',
        typeId: 'insurance',
        label: '保险',
        createdAt: now,
        updatedAt: now,
      );
      final parsed = parseOcr(
        'insurance',
        lines([
          '机动车交通事故责任强制保险单（电子保单）',
          '保险单号： 1234567890123456789012',
          '被保险人张三',
        ]),
      );
      final applied = applyParsedToRecord(doc, parsed);
      expect(applied.number, '1234567890123456789012');
      expect(applied.fields['policy_number'], '1234567890123456789012');
      expect(numberFieldByType['insurance'], 'policy_number');
      expect(coreCoveredFieldKeys('insurance'), contains('policy_number'));
    });

    test('无单号时 policy_number 与证件号码都留空', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '机动车交通事故责任强制保险单（电子保单）',
          '被保险人张三',
          '保险期间2026年1月1日 至 2027年1月1日',
        ]),
      );
      expect(parsed.field('policy_number'), isNull);
      final now = DateTime.now();
      final doc = DocumentRecord(
        id: '1',
        typeId: 'insurance',
        label: '保险',
        createdAt: now,
        updatedAt: now,
      );
      expect(applyParsedToRecord(doc, parsed).number, isEmpty);
    });

    test('旁边的号不认：投保确认码 / 业务流水号 / 参考号都不当保单号', () {
      final parsed = parseOcr(
        'insurance',
        lines([
          '机动车交通事故责任强制保险单（电子保单）',
          '投保确认时间： 2026-01-21 15:09:57 收付确认时间： 2026-01-21 15:16:50',
          '业务流水号： gstbcg20260578310121 参考号/支票号：',
          '投保确认码： 02GPIC330026011648979810034247',
          '被保险人张三',
        ]),
      );
      expect(parsed.field('policy_number'), isNull);
    });
  });

  group('车牌校验（第 7 条，宽松）', () {
    test('普通车牌与新能源车牌通过', () {
      expect(validatePlateNumber('京A12345'), isNull);
      expect(validatePlateNumber('沪D123456'), isNull);
    });

    test('格式不对只标请核对（不卡保存）', () {
      expect(validatePlateNumber('京A1234'), '车牌格式可能不正确，请核对');
      expect(validatePlateNumber('ABC123'), '车牌格式可能不正确，请核对');
    });
  });

  group('证件类型自动识别：保险（第 7 条）', () {
    test('保单（含被保险人身份证号）判保险，不判身份证', () {
      expect(
        detectDocumentType([
          '机动车交通事故责任强制保险',
          '保单号PD202600000001',
          '示例财产保险股份有限公司',
          '被保险人张三',
          '110101199001011237',
          '保险期间2026年1月1日 至 2027年1月1日',
          '保险费1234.56元',
        ]),
        'insurance',
      );
    });

    test('社保卡的“社会保险”不判成保单', () {
      expect(
        detectDocumentType([
          '中华人民共和国社会保障卡',
          '社会保障号码110101199001011237',
          '社会保险',
          '发卡机构示例市社会保障局',
        ]),
        'social_security',
      );
    });

    test('“保单”是强信号，单字即判保险', () {
      expect(detectDocumentType(['保单']), 'insurance');
    });
  });
}
