import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/services/ocr/ocr_models.dart';
import 'package:id_wallet/services/ocr/parser_registry.dart';
import 'package:id_wallet/services/ocr/text_utils.dart';
import 'package:id_wallet/services/ocr/validators.dart';

/// 银行卡号浮雕误读找回：中行长城环球通信用卡（浮雕银字印在长城
/// 风景图上）卡号认不出——Vision 常把多个数字读成易混字母，或把
/// 一行卡号断成多行。卡号一律按 Luhn 现算的测试号，与任何真实
/// 卡号无关。
List<OcrLine> lines(List<String> texts, {double confidence = 0.9}) =>
    texts.map((t) => OcrLine(text: t, confidence: confidence)).toList();

/// 15 位前缀 + 一位校验位，算出 Luhn 有效的 16 位 Visa 测试号。
String luhnValid16(String prefix15) {
  for (var d = 0; d <= 9; d++) {
    final candidate = '$prefix15$d';
    if (luhnCheck(candidate)) return candidate;
  }
  throw StateError('无法为前缀 $prefix15 算出 Luhn 校验位');
}

/// 19 位银联测试号（62 开头），与任何真实卡号无关。
String luhnValid19(String prefix18) {
  for (var d = 0; d <= 9; d++) {
    final candidate = '$prefix18$d';
    if (luhnCheck(candidate)) return candidate;
  }
  throw StateError('无法为前缀 $prefix18 算出 Luhn 校验位');
}

String grouped(String digits) {
  final buf = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && i % 4 == 0) buf.write(' ');
    buf.write(digits[i]);
  }
  return buf.toString();
}

/// 中行卡正面模拟识别行（按卡面印字顺序）：中国银行 / BANK OF CHINA /
/// CREDIT / 长城环球通信用卡 / 浮雕卡号 / VALID THRU 06/31 / VISA。
List<String> bocFront(String numberLine) => [
      '中国银行',
      'BANK OF CHINA',
      'CREDIT',
      '长城环球通信用卡',
      numberLine,
      'VALID THRU 06/31',
      'MONTH/YEAR',
      'VISA',
      'Platinum',
    ];

void main() {
  group('银行卡号浮雕误读找回', () {
    test('单行 3 处可正确纠回的误读（8->B、8->b、1->I），有卡面上下文时捡回', () {
      // 前缀含两个 8 和多个 1；三处误读都映射回原数字，纠后过 Luhn。
      final number = luhnValid16('488111111111111');
      final broken = grouped(number)
          .replaceFirst('8', 'B')
          .replaceFirst('8', 'b')
          .replaceFirst('1', 'I');
      final texts = bocFront(broken);
      expect(pickBestBankCardNumber([lines(texts)])?.value, number);
      final parsed = parseOcr('bank_card', lines(texts));
      expect(parsed.valueOf('card_number'), number);
      // 有效期、卡组织、卡类不受影响。
      expect(parsed.valueOf('expiry_date'), '06/31');
      expect(parsed.valueOf('card_scheme'), 'Visa');
      expect(parsed.valueOf('card_type'), '信用卡');
    });

    test('19 位卡 3 处可正确纠回的误读，有上下文时同样捡回', () {
      final number = luhnValid19('622100123456789012');
      final broken = grouped(number)
          .replaceFirst('2', 'Z')
          .replaceFirst('8', 'B')
          .replaceFirst('1', 'I');
      final texts = [
        '嘉兴银行',
        '人民币借记卡',
        broken,
        'VALID THRU 01/27',
        'UnionPay 银联',
      ];
      expect(pickBestBankCardNumber([lines(texts)])?.value, number);
    });

    test('无上下文时 3 处误读仍不收（不猜号的门守住）', () {
      final number = luhnValid16('488111111111111');
      final broken = grouped(number)
          .replaceFirst('8', 'B')
          .replaceFirst('8', 'b')
          .replaceFirst('1', 'I');
      expect(pickBestBankCardNumber([lines([broken])]), isNull);
    });

    test('卡号断成 4 行、其中一组含误读字母时拼回', () {
      final number = luhnValid16('488111111111111');
      final groups = [
        number.substring(0, 4),
        number.substring(4, 8),
        number.substring(8, 12).replaceFirst('1', 'I'),
        number.substring(12, 16),
      ];
      final texts = [
        '中国银行',
        'BANK OF CHINA',
        'CREDIT',
        '长城环球通信用卡',
        ...groups,
        'VALID THRU 06/31',
        'VISA',
      ];
      expect(pickBestBankCardNumber([lines(texts)])?.value, number);
    });

    test('卡号断成两行、后半含误读字母时拼回', () {
      final number = luhnValid16('488111111111111');
      final firstHalf = grouped(number.substring(0, 8));
      final secondHalf =
          grouped(number.substring(8)).replaceFirst('1', 'I');
      final texts = [
        '中国银行',
        'CREDIT',
        firstHalf,
        secondHalf,
        'VALID THRU 06/31',
        'VISA',
      ];
      expect(pickBestBankCardNumber([lines(texts)])?.value, number);
    });

    test('7 被读成 T（旧易混表外）时仍能捡回', () {
      final number = luhnValid16('478111111111111');
      final broken = grouped(number).replaceFirst('7', 'T');
      final texts = bocFront(broken);
      expect(pickBestBankCardNumber([lines(texts)])?.value, number);
    });

    test('映射错的误读（6->b 纠成 8）+ 两处正确误读：纠后过不了 Luhn，仍留空', () {
      final number = luhnValid16('486811111111111');
      final broken = grouped(number)
          .replaceFirst('6', 'b')
          .replaceFirst('8', 'B')
          .replaceFirst('1', 'I');
      final texts = bocFront(broken);
      expect(pickBestBankCardNumber([lines(texts)]), isNull);
      // 类型和有效期不受影响，卡号只留空、不填错号。
      final parsed = parseOcr('bank_card', lines(texts));
      expect(parsed.valueOf('card_number'), isNull);
      expect(parsed.valueOf('expiry_date'), '06/31');
    });
  });
}
